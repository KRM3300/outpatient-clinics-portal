/*******************************************************
 * ربط شيت «تسجيل المفاصل الصناعية (الردود)» بحجز البرامج — قسم في آخر ملف OpsCoord.gs
 * - الشيت (ردود نموذج Google) والمنصة متطابقان في الاتجاهين:
 *   · تسجيل جديد في النموذج ← طلب في «حجز البرامج» (برنامج استبدال المفاصل، المصدر «نموذج المفاصل»).
 *   · حجز مفاصل من صفحة المرضى ← صف في الشيت.
 *   · الحالة من المنصة (تم/لم يتم + الملاحظة) ← الشيت (DONE/NOT DONE في J، الملاحظة في K).
 *   · الحالة من الشيت ← المنصة (اسم الموظف «من شيت المفاصل»، بدون رسالة واتساب).
 * - الربط بعمود «رقم طلب المنصة» (L) في الشيت، و«حالة الشيت» في تبويب حجز البرامج (آخر قيمة متزامنة).
 * - يشتغل مع كل إرسال للنموذج ومع مشغّل كل 10 دقائق (jointsSetup مرة وحدة).
 ********************************************************/
const JOINTS = {
  SHEET_ID: '15H9xJWRw0QIfFp4BH0TVJNdJ997ufsDiTncHz_NOTD0',
  PROGRAM: 'برنامج استبدال المفاصل',
  SRC: 'نموذج المفاصل',
  ACTOR: 'من شيت المفاصل',
  COL: { ts: 1, name: 2, nid: 3, age: 4, gender: 5, file: 6, mobile: 7, dob: 8, city: 9, status: 10, note: 11, ref: 12 },
  REF_HEAD: 'رقم طلب المنصة'
};

function jointsSheet_() {
  const ss = SpreadsheetApp.openById(JOINTS.SHEET_ID);
  const sh = ss.getSheets().filter(s => s.getFormUrl && s.getFormUrl())[0] || ss.getSheets()[0];
  if (String(sh.getRange(1, JOINTS.COL.ref).getValue()).trim() !== JOINTS.REF_HEAD) sh.getRange(1, JOINTS.COL.ref).setValue(JOINTS.REF_HEAD);
  return sh;
}
const jointsToSheet_ = s => (s === 'تم' ? 'DONE' : s === 'لم يتم' ? 'NOT DONE' : '');
const jointsFromSheet_ = v => { const x = String(v || '').trim().toUpperCase(); return x === 'DONE' ? 'تم' : x === 'NOT DONE' ? 'لم يتم' : ''; };

/* المزامنة في الاتجاهين (تسجيلات جديدة + تغيّر الحالة في الشيت) */
function jointsSync() {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(25000)) return 'busy';
  try {
    const js = jointsSheet_();
    const last = js.getLastRow();
    if (last < 2) return 'empty';
    const C = JOINTS.COL;
    const rows = js.getRange(2, 1, last - 1, C.ref).getValues();
    const prog = opsSheet_(OPS.SHEET_PROG);
    ['تاريخ الميلاد', 'المدينة', 'حالة الشيت'].forEach(n => opsEnsureCol_(prog, n));
    const h = getHeaders_(prog);
    const c = n => opsCol_(h, n);
    const pl = prog.getLastRow();
    const pv = pl >= 2 ? prog.getRange(2, 1, pl - 1, h.length).getValues() : [];
    const byRef = {};
    pv.forEach((r, i) => { byRef[String(r[c('رقم الطلب') - 1]).trim()] = 2 + i; });
    let added = 0, updated = 0;
    rows.forEach((r, i) => {
      if (!(r[C.ts - 1] instanceof Date)) return;
      const ref = String(r[C.ref - 1] || '').trim();
      const sStatus = jointsFromSheet_(r[C.status - 1]);
      const sNote = opsClean_(r[C.note - 1], 400);
      const sKey = jointsToSheet_(sStatus) + '|' + sNote;
      if (!ref) {
        const note = sNote || (sStatus === 'لم يتم' ? 'مسجل في شيت المفاصل' : '');
        const newRef = opsAppend_(prog, 'B', {
          'طابع زمني': r[C.ts - 1], 'البرنامج': JOINTS.PROGRAM, 'الاسم': opsClean_(r[C.name - 1], 120),
          'رقم الهوية': "'" + opsDigits_(r[C.nid - 1]), 'رقم الجوال': "'" + opsMobile_(r[C.mobile - 1]),
          'رقم الملف': "'" + opsDigits_(r[C.file - 1]), 'العمر': opsClean_(r[C.age - 1], 10), 'الجنس': opsClean_(r[C.gender - 1], 10),
          'تاريخ الميلاد': "'" + opsClean_(r[C.dob - 1] instanceof Date ? Utilities.formatDate(r[C.dob - 1], 'Asia/Riyadh', 'yyyy-MM-dd') : r[C.dob - 1], 20),
          'المدينة': opsClean_(r[C.city - 1], 60), 'حالة الطلب': sStatus, 'ملاحظة التنسيق': sStatus ? note : '',
          'اسم الموظف': sStatus ? JOINTS.ACTOR : '',
          'المصدر': JOINTS.SRC, 'حالة الشيت': sKey
        });
        js.getRange(2 + i, C.ref).setValue(newRef);
        added++;
        return;
      }
      const pr = byRef[ref];
      if (!pr) return;
      const pRow = pv[pr - 2];
      if (String(pRow[c('حالة الشيت') - 1] || '') === sKey) return; // ما تغيّر شي في الشيت
      if (!sStatus) { prog.getRange(pr, c('حالة الشيت')).setValue(sKey); return; }
      prog.getRange(pr, c('حالة الطلب')).setValue(sStatus);
      prog.getRange(pr, c('ملاحظة التنسيق')).setValue(sNote || (sStatus === 'لم يتم' ? 'مسجل في شيت المفاصل' : ''));
      prog.getRange(pr, c('اسم الموظف')).setValue(JOINTS.ACTOR);
      prog.getRange(pr, c('تاريخ تغيير الحالة')).setValue(new Date());
      prog.getRange(pr, c('حالة الشيت')).setValue(sKey);
      updated++;
    });
    // حجوزات المفاصل من صفحة المرضى اللي ما لها صف في الشيت
    const inSheet = {};
    rows.forEach(r => { const x = String(r[C.ref - 1] || '').trim(); if (x) inSheet[x] = 1; });
    const out = [];
    pv.forEach((r, i) => {
      const ref = String(r[c('رقم الطلب') - 1]).trim();
      if (!ref || inSheet[ref] || String(r[c('البرنامج') - 1]).trim() !== JOINTS.PROGRAM || String(r[c('المصدر') - 1]).trim() === JOINTS.SRC) return;
      const st = opsClean_(r[c('حالة الطلب') - 1], 20), nt = opsClean_(r[c('ملاحظة التنسيق') - 1], 400);
      const row = new Array(C.ref).fill('');
      row[C.ts - 1] = r[c('طابع زمني') - 1]; row[C.name - 1] = r[c('الاسم') - 1]; row[C.nid - 1] = "'" + opsDigits_(r[c('رقم الهوية') - 1]);
      row[C.age - 1] = r[c('العمر') - 1] || ''; row[C.gender - 1] = r[c('الجنس') - 1] || ''; row[C.file - 1] = c('رقم الملف') ? "'" + opsDigits_(r[c('رقم الملف') - 1]) : '';
      row[C.mobile - 1] = "'" + opsMobile_(r[c('رقم الجوال') - 1]); row[C.dob - 1] = "'" + opsClean_(r[c('تاريخ الميلاد') - 1], 20);
      row[C.city - 1] = c('المدينة') ? r[c('المدينة') - 1] : ''; row[C.status - 1] = jointsToSheet_(st); row[C.note - 1] = st ? nt : ''; row[C.ref - 1] = ref;
      out.push(row);
      prog.getRange(2 + i, c('حالة الشيت')).setValue(jointsToSheet_(st) + '|' + (st ? nt : ''));
    });
    if (out.length) js.getRange(js.getLastRow() + 1, 1, out.length, C.ref).setValues(out);
    SpreadsheetApp.flush();
    if (added || updated || out.length) opsDropCache_();
    return 'added=' + added + ' updated=' + updated + ' toSheet=' + out.length;
  } finally {
    lock.releaseLock();
  }
}

/* من المنصة للشيت: بعد حفظ الحالة في opsUpdate_ لطلب مفاصل */
function jointsPush_(ref, status, note) {
  try {
    const js = jointsSheet_();
    const last = js.getLastRow();
    if (last < 2) return;
    const refs = js.getRange(2, JOINTS.COL.ref, last - 1, 1).getValues();
    const i = refs.findIndex(r => String(r[0]).trim() === String(ref).trim());
    if (i < 0) return;
    js.getRange(2 + i, JOINTS.COL.status, 1, 2).setValues([[jointsToSheet_(status), note]]);
    const prog = opsSheet_(OPS.SHEET_PROG);
    const h = getHeaders_(prog), c = n => opsCol_(h, n);
    if (!c('حالة الشيت')) return;
    const pr = prog.getRange(2, c('رقم الطلب'), Math.max(prog.getLastRow() - 1, 1), 1).getValues().findIndex(r => String(r[0]).trim() === String(ref).trim());
    if (pr >= 0) prog.getRange(2 + pr, c('حالة الشيت')).setValue(jointsToSheet_(status) + '|' + note);
  } catch (err) {
    console.log('jointsPush ' + (err && err.stack || err));
  }
}

/* تشغيل مرة وحدة من المحرر: مزامنة أولى + المشغلات (إرسال النموذج وكل 10 دقائق) */
function jointsSetup() {
  ScriptApp.getProjectTriggers().filter(t => t.getHandlerFunction() === 'jointsSync').forEach(t => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger('jointsSync').forSpreadsheet(JOINTS.SHEET_ID).onFormSubmit().create();
  ScriptApp.newTrigger('jointsSync').timeBased().everyMinutes(10).create();
  return jointsSync();
}
