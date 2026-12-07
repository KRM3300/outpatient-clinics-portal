/*******************************************************
 * نسخة التقارير الداخلية (تقييم الأداء) — قسم في آخر ملف OpsCoord.gs
 * - المصدر: Supabase (جدول opd_perf_reports) يرسل كل تقرير جديد عند حفظه (pg_net) بنفس المفتاح السري.
 * - التخزين: ملف مستقل «التقارير الداخلية – تقييم الأداء» في درايف صاحب السكربت (يُنشأ تلقائياً، غير مشارك مع أحد).
 * - نسخة احتياطية فقط: المرجع والاحتساب في المنصة. المفتاح رقم التقرير (لا يتكرر).
 ********************************************************/
const PERF = {
  PROP_ID: 'PERF_SHEET_ID',
  FILE: 'التقارير الداخلية – تقييم الأداء',
  TAB: 'التقارير',
  HEAD: ['رقم التقرير', 'تاريخ التقرير', 'الموظف', 'النوع', 'البنود', 'ملاحظات', 'كاتب التقرير', 'وقت النسخ']
};

function perfSheet_() {
  const props = PropertiesService.getScriptProperties();
  let id = props.getProperty(PERF.PROP_ID), ss = null;
  if (id) { try { ss = SpreadsheetApp.openById(id); } catch (e) { ss = null; } }
  if (!ss) { ss = SpreadsheetApp.create(PERF.FILE); props.setProperty(PERF.PROP_ID, ss.getId()); }
  let sh = ss.getSheetByName(PERF.TAB);
  if (!sh) { sh = ss.getSheets()[0]; sh.setName(PERF.TAB); }
  if (sh.getLastRow() === 0) { sh.appendRow(PERF.HEAD); sh.setFrozenRows(1); sh.setRightToLeft(true); }
  return sh;
}

function perfPortal_(req) {
  try {
    if (String(req.action) !== 'perfCopy') return { ok: false, error: 'unknown_action' };
    const list = Array.isArray(req.reports) ? req.reports : [req.report];
    const lock = LockService.getScriptLock();
    lock.waitLock(20000);
    try {
      const sh = perfSheet_();
      const last = sh.getLastRow();
      const have = new Set(last > 1 ? sh.getRange(2, 1, last - 1, 1).getValues().map(r => String(r[0])) : []);
      const c = v => { const s = String(v === null || v === undefined ? '' : v).replace(/\s+/g, ' ').trim().slice(0, 2000); return /^[=+\-@]/.test(s) ? "'" + s : s; };
      const rows = [];
      list.forEach(o => {
        if (!o || !o.id || have.has(String(o.id))) return;
        have.add(String(o.id));
        rows.push([c(o.id), c(o.date), c(o.staff), o.kind === 'positive' ? 'إيجابي' : o.kind === 'negative' ? 'سلبي' : c(o.kind),
                   c((o.items || []).join(' • ')), c(o.notes), c(o.author), Utilities.formatDate(new Date(), 'Asia/Riyadh', 'yyyy-MM-dd HH:mm')]);
      });
      if (rows.length) sh.getRange(sh.getLastRow() + 1, 1, rows.length, PERF.HEAD.length).setValues(rows);
      return { ok: true, data: { added: rows.length } };
    } finally { lock.releaseLock(); }
  } catch (err) {
    console.log('perf ' + (err && err.stack || err));
    return { ok: false, error: String(err && err.message || err) };
  }
}
