/*******************************************************
 * التقارير الطبية — قسم في آخر ملف OpsCoord.gs بسكربت شيت «OPD Services Responses»
 * (إضافة فقط — لا يغيّر أي منطق موجود)
 *
 * - المنصة: صفحة «التقارير الطبية» عبر دالة Supabase الوسيطة medreports بنفس المفتاح السري.
 * - التقارير تُحفظ نصاً في شيت مستقل «التقارير الطبية – العيادات الخارجية» في درايف صاحب السكربت
 *   (يُنشأ تلقائياً أول مرة). تبويب لكل نوع. ملف PDF لا يُحفظ؛ يُبنى على جهاز الموظف عند الحاجة.
 * - المدير يرى كل التقارير، والموظف يرى ما أصدره فقط (التحقق من الصلاحية في دالة Supabase).
 * - رقم التقرير: AUD-2026-0001 (سمعيات) / OPT-2026-0001 (بصريات)، تسلسل سنوي.
 ********************************************************/
const REP = {
  PROP_ID: 'REPORTS_SHEET_ID',
  FILE: 'التقارير الطبية – العيادات الخارجية',
  KINDS: {
    audio: { tab: 'السمعيات', prefix: 'AUD' },
    optic: { tab: 'البصريات', prefix: 'OPT' }
  },
  HEAD: ['رقم التقرير', 'تاريخ الإصدار', 'أصدره', 'معرف الحساب', 'اسم المريض', 'رقم الملف', 'العمر', 'الجنس', 'جهة التحويل', 'الخلاصة', 'البيانات'],
  MAX_JSON: 40000,
  LIST_MAX: 300
};

function repBook_() {
  const props = PropertiesService.getScriptProperties();
  const id = props.getProperty(REP.PROP_ID);
  if (id) return SpreadsheetApp.openById(id);
  const ss = SpreadsheetApp.create(REP.FILE);
  props.setProperty(REP.PROP_ID, ss.getId());
  const first = ss.getSheets()[0];
  Object.keys(REP.KINDS).forEach(k => repSheet_(ss, k));
  ss.deleteSheet(first);
  return ss;
}

function repSheet_(ss, kind) {
  const k = REP.KINDS[kind];
  if (!k) throw new Error('نوع تقرير غير معروف');
  let sh = ss.getSheetByName(k.tab);
  if (sh) return sh;
  sh = ss.insertSheet(k.tab);
  sh.getRange(1, 1, 1, REP.HEAD.length).setValues([REP.HEAD]).setFontWeight('bold').setBackground('#0f3a57').setFontColor('#ffffff');
  sh.setFrozenRows(1);
  sh.setRightToLeft(true);
  sh.getRange(2, 1, sh.getMaxRows() - 1, REP.HEAD.length).setNumberFormat('@');
  sh.setColumnWidth(REP.HEAD.length, 120);
  return sh;
}

function repClean_(v, max) {
  return String(v === null || v === undefined ? '' : v).replace(/\s+/g, ' ').trim().slice(0, max || 200);
}

function repPortal_(req) {
  try {
    const a = String(req.action || '');
    if (a === 'repSave') return { ok: true, data: repSave_(req) };
    if (a === 'repList') return { ok: true, data: repList_(req) };
    if (a === 'repGet') return { ok: true, data: repGet_(req) };
    return { ok: false, error: 'unknown_action' };
  } catch (err) {
    console.log('rep ' + req.action + ': ' + (err && err.stack || err));
    return { ok: false, error: String(err && err.message || err) };
  }
}

function repAllowed_(req, kind) {
  if (!REP.KINDS[kind]) throw new Error('نوع تقرير غير معروف');
  if (req.admin === true) return;
  if ((req.kinds || []).indexOf(kind) === -1) throw new Error('ليس لديك صلاحية هذا النوع من التقارير');
}

function repSave_(req) {
  const kind = String(req.kind || '');
  repAllowed_(req, kind);
  const uid = repClean_(req.uid, 60), by = repClean_(req.actor, 80);
  if (!uid || !by) throw new Error('تعذر تحديد الموظف');
  const d = req.data && typeof req.data === 'object' ? req.data : null;
  if (!d) throw new Error('بيانات التقرير ناقصة');
  const name = repClean_(d.pt_name, 120);
  if (name.length < 3) throw new Error('اكتب اسم المريض');
  const json = JSON.stringify(d);
  if (json.length > REP.MAX_JSON) throw new Error('التقرير أكبر من المسموح');
  const lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try {
    const ss = repBook_(), sh = repSheet_(ss, kind);
    const now = new Date();
    const year = Utilities.formatDate(now, 'Asia/Riyadh', 'yyyy');
    const prefix = REP.KINDS[kind].prefix + '-' + year + '-';
    const last = sh.getLastRow();
    let n = 0;
    if (last >= 2) {
      const refs = sh.getRange(Math.max(2, last - 50), 1, Math.min(51, last - 1), 1).getValues();
      refs.forEach(r => { const s = String(r[0]); if (s.indexOf(prefix) === 0) n = Math.max(n, parseInt(s.slice(prefix.length), 10) || 0); });
    }
    const ref = prefix + ('000' + (n + 1)).slice(-4);
    const at = Utilities.formatDate(now, 'Asia/Riyadh', 'yyyy-MM-dd HH:mm');
    const row = last + 1;
    if (row > sh.getMaxRows()) sh.insertRowsAfter(sh.getMaxRows(), 200);
    sh.getRange(row, 1, 1, REP.HEAD.length).setNumberFormat('@').setValues([[ref, at, by, uid, name,
      repClean_(d.pt_number, 40), repClean_(d.age, 20), repClean_(d.sex, 20),
      repClean_(d.referral_source, 120), repClean_(req.summary, 300), json]]);
    return { ref: ref, at: at, by: by };
  } finally {
    lock.releaseLock();
  }
}

function repRows_(kind) {
  const ss = repBook_(), sh = repSheet_(ss, kind);
  const last = sh.getLastRow();
  if (last < 2) return [];
  return sh.getRange(2, 1, last - 1, REP.HEAD.length).getValues();
}

function repList_(req) {
  const q = repClean_(req.q, 80).toLowerCase();
  const kinds = Object.keys(REP.KINDS).filter(k => req.admin === true || (req.kinds || []).indexOf(k) !== -1);
  let out = [];
  kinds.forEach(kind => {
    repRows_(kind).forEach(r => {
      if (req.admin !== true && String(r[3]) !== String(req.uid)) return;
      if (q && [r[0], r[4], r[5], r[1], r[2]].join(' ').toLowerCase().indexOf(q) === -1) return;
      out.push({ ref: String(r[0]), kind: kind, at: String(r[1]), by: String(r[2]), name: String(r[4]), file: String(r[5]), summary: String(r[9]) });
    });
  });
  out.sort((a, b) => (a.at < b.at ? 1 : a.at > b.at ? -1 : 0));
  return { rows: out.slice(0, REP.LIST_MAX), total: out.length };
}

function repGet_(req) {
  const ref = repClean_(req.ref, 30).toUpperCase();
  const kind = Object.keys(REP.KINDS).filter(k => ref.indexOf(REP.KINDS[k].prefix + '-') === 0)[0];
  if (!kind) throw new Error('رقم تقرير غير صحيح');
  repAllowed_(req, kind);
  const r = repRows_(kind).filter(x => String(x[0]) === ref)[0];
  if (!r) throw new Error('التقرير غير موجود');
  if (req.admin !== true && String(r[3]) !== String(req.uid)) throw new Error('التقرير غير موجود');
  let data = {};
  try { data = JSON.parse(String(r[10] || '{}')); } catch (e) { data = {}; }
  return { ref: ref, kind: kind, at: String(r[1]), by: String(r[2]), data: data };
}

/* تشغيل من المحرر للتجربة فقط: يحذف صفوف المرضى التجريبيين (الاسم يبدأ بـ «اختبار») */
function repClearTests() {
  const id = PropertiesService.getScriptProperties().getProperty(REP.PROP_ID);
  if (!id) return 'لا يوجد ملف';
  const ss = SpreadsheetApp.openById(id);
  let n = 0;
  Object.keys(REP.KINDS).forEach(k => {
    const sh = ss.getSheetByName(REP.KINDS[k].tab);
    if (!sh) return;
    for (let i = sh.getLastRow(); i >= 2; i--) {
      if (String(sh.getRange(i, 5).getValue()).indexOf('اختبار') === 0) { sh.deleteRow(i); n++; }
    }
  });
  return 'حُذف ' + n;
}
