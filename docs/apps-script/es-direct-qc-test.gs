
/* ===== لمشروع الاختبار فقط (ما يُنسخ للسكربت الشغال): منصة وهمية بدل الحقيقية، وتجربة الكتابة في الشيت والرجوع ===== */
var QC = null;
function esCall_(a, b) {
  if (!QC) throw new Error('gate 503');
  if (a === 'submit') { const ref = String(200001 + QC.req.length); QC.req.push(qcReq_(ref, b.data.name, b.data.nid, { extra: b.data.extra, notes: b.data.notes })); return { ok: true, ref: ref }; }
  if (a === 'export') return { ok: true, data: { at: new Date().toISOString(), requests: QC.req.filter(r => r.updated_at >= b.since), messages: [], notes: [] } };
  if (a === 'byNid') return { ok: true, data: [] };
  if (a === 'live') { QC.live = b.on; return { ok: true }; }
  QC[a] = b.data; return { ok: true };
}
function qcReq_(ref, name, nid, x) {
  return Object.assign({ ref: ref, sheet: 'تجديد الموعد', service: 'تجديد الموعد', source: 'صفحة المريض', created_at: new Date().toISOString(), name: name, nid: nid, dob: '1990-01-01', mobile: '0500000001', clinic: 'الباطنية', period: '', doctor: '',
    reason: '', appt_date: '', notes: '', employer: '', visit_date: '', arrival: '', end_time: '', status: '', staff_note: '', employee: '', final_at: null, idem_key: 'k' + ref, extra: {}, updated_at: new Date().toISOString() }, x || {});
}
function qcRun() {
  const p = PropertiesService.getScriptProperties(), keep = p.getProperties(), ss = SpreadsheetApp.getActiveSpreadsheet(), sh = ss.getSheetByName('تجديد الموعد');
  const out = [], ok = (n, c) => out.push((c ? 'ok   ' : 'FAIL ') + n), from = sh.getLastRow(), h = sh.getRange(1, 1, 1, sh.getLastColumn()).getValues()[0].map(x => String(x).trim()), c = n => h.indexOf(n) + 1;
  const put = (row, o) => Object.keys(o).forEach(k => sh.getRange(row, c(k)).setValue(o[k])), get = (row, k) => sh.getRange(row, c(k)).getValue(), rowOf = k => { for (let r = sh.getLastRow(); r > from; r--) if (String(get(r, 'رقم صف الرد الخام')) === String(k)) return r; return 0; };
  const A = from + 1, B = from + 2, old = ss.getSheetByName(ES.QUEUE);
  if (old) ss.deleteSheet(old);
  try {
    [['مريض تجربة ألف', '1000000011'], ['مريض تجربة باء', '1000000012']].forEach((x, i) => put(from + 1 + i, { 'طابع زمني': new Date(), 'الإسم رباعي': x[0], 'رقم الهوية': x[1], 'تاريخ الميلاد': new Date(1990, 0, 1), 'رقم صف الرد الخام': 57 }));
    sh.getRange(A, c('حالة الطلب'), 2, 1).setDataValidation(SpreadsheetApp.newDataValidation().requireValueInList(['تم', 'لم يتم'], true).setAllowInvalid(false).build());
    sh.getRange(A, c('اسم الموظف'), 2, 1).setDataValidation(SpreadsheetApp.newDataValidation().requireValueInList(['قديم'], true).setAllowInvalid(false).build());
    ok('تاريخ الميلاد من خلية تاريخ', esText_(get(A, 'تاريخ الميلاد')) === '1990-01-01');
    p.setProperties({ ES_DIRECT: 'on', ES_LAST_EXPORT: new Date(Date.now() - 6e4).toISOString() }); p.deleteProperty('ES_SYNC');
    QC = { req: [qcReq_('57', 'مريض تجربة ألف', '1000000011', { status: 'تم', employee: 'موظف جديد', final_at: new Date().toISOString() }), qcReq_('200002', 'مريض تجربة جيم', '1000000013', { notes: '-1+1', extra: { fp: 'F', verify: 'رقم جديد', requester: 'صاحب الملف' }, source: 'المساعد الذكي' })] };
    esNightly();
    ok('المكرر: صف صاحبه فقط', get(A, 'حالة الطلب') === 'تم' && get(A, 'اسم الموظف') === 'موظف جديد' && get(B, 'حالة الطلب') === '' && get(B, 'الإسم رباعي') === 'مريض تجربة باء');
    ok('بيانات المراجع ما انلمست', get(A, 'تاريخ الميلاد') instanceof Date && String(get(A, 'رقم الهوية')) === '1000000011');
    const C = rowOf(200002);
    ok('صف جديد كامل', C === from + 3 && get(C, 'التحقق') === 'رقم جديد' && get(C, 'مصدر الطلب') === 'المساعد الذكي' && get(C, 'بصمة الطلب') === 'F');
    ok('نص يبدأ بـ - مو معادلة', !sh.getRange(C, c('ملاحظات أو طلبات خاصة')).getFormula() && get(C, 'ملاحظات أو طلبات خاصة') === '-1+1');
    esNightly(); ok('إعادة التحديث ما تكرر', sh.getLastRow() === from + 3);
    const form = { service: 'تجديد الموعد', name: 'مريض تجربة دال', nid: '1000000014', dob: '1990-01-01', mobile: '0500000001', clinic: 'الباطنية', reason: 'x', notes: 'تجربة ' + Utilities.getUuid() };
    const n0 = QC.req.length, r1 = esSubmit_(form, 'صفحة المريض'); ok('حفظ مباشر', !!r1.ref && QC.req.length === n0 + 1);
    const g = QC; QC = null;
    const f2 = Object.assign({}, form, { nid: '1000000015', name: 'مريض تجربة هاء' }), w1 = esSubmit_(f2, 'صفحة المريض'), w2 = esSubmit_(f2, 'صفحة المريض');
    ok('انقطاع: رقم مؤقت ثابت', w1.queued && /^W/.test(w1.ref) && w1.ref === w2.ref);
    ok('المنصة طايحة: المعلّق يبقى', esFlush().left === 2);
    const e = esRollback(); ok('رجوع طارئ ينزّل المعلّق', e.emergency === true && !esOn_() && rowOf(w1.ref) > 0);
    // موظف عدّل في الشيت وقت الانقطاع، والمنصة فيها حفظ أقدم لنفس الصف، وصف ثاني ما لمسه أحد
    put(A, { 'حالة الطلب': 'لم يتم' });
    g.req[0].was = { status: 'تم', employee: 'موظف جديد', note: '' }; g.req[0].updated_at = new Date().toISOString();
    Object.assign(g.req[1], { was: { status: '', employee: '', note: '' }, status: 'تم', employee: 'موظف جديد', final_at: new Date().toISOString(), updated_at: new Date().toISOString() });
    // طلب وصل المنصة وانقطع رده: نزل برقمه المؤقت، فياخذ رقم المنصة في نفس الصف
    g.req.push(qcReq_('200050', f2.name, f2.nid, { extra: { temp: w1.ref } }));
    QC = g; const s = esFlush(); ok('يكمّل لحاله بعد رجوع المنصة', s.done === true && QC.live === false && !p.getProperty('ES_SYNC') && rowOf(r1.ref) > 0);
    ok('شغل الموظف في الشيت باقي', get(A, 'حالة الطلب') === 'لم يتم' && get(rowOf(200002), 'حالة الطلب') === 'تم');
    ok('انقطاع الرد: صف واحد برقم المنصة', rowOf(w1.ref) === 0 && rowOf(200050) > 0);
    out.push('rows ' + (sh.getLastRow() - from) + ' ' + JSON.stringify(e) + JSON.stringify(s));
  } catch (x) { out.push('FAIL ' + x + ' ' + x.stack); }
  finally {
    if (sh.getLastRow() > from) sh.deleteRows(from + 1, sh.getLastRow() - from);
    const q = ss.getSheetByName(ES.QUEUE); if (q) ss.deleteSheet(q);
    ['ES_DIRECT', 'ES_SYNC', 'ES_OFF_AT', 'ES_LAST_EXPORT'].forEach(k => (keep[k] ? p.setProperty(k, keep[k]) : p.deleteProperty(k)));
  }
  console.log(out.join('\n'));
}
