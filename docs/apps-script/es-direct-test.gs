/* تجربة الحفظ المباشر على نسخة الاختبار فقط، ببيانات وهمية. ما يُركّب في السكربت الشغال */
const EST = { SHEET: 'تجديد الموعد', ROWS: 6000, TAG: 'مريض تجربة' };
function estGuard_() { if (SpreadsheetApp.getActiveSpreadsheet().getName().indexOf('اختبار') === -1) throw new Error('هذي مو نسخة الاختبار'); }
function estReq_(o) {
  return Object.assign({ service: 'تجديد الموعد', name: EST.TAG + ' جديد', nid: '1' + '000000009', dob: '1990-01-01', mobile: '05' + '00000001', clinic: 'الباطنية', reason: 'ظرف', notes: '' }, o || {});
}
function estHead_(sh) { return sh.getRange(1, 1, 1, sh.getLastColumn()).getValues()[0].map(x => String(x || '').replace(/\s+/g, ' ').trim()); }

/* 1: يعبّي 6000 طلب وهمي، ينسخها للمنصة، ثم يحوّل ويقيس مدة القفل */
function estOne() {
  estGuard_();
  const p = PropertiesService.getScriptProperties(), ss = SpreadsheetApp.getActiveSpreadsheet(), sh = ss.getSheetByName(EST.SHEET), h = estHead_(sh);
  p.setProperty('EST_FIRST', String(sh.getLastRow() + 1));
  const rows = [];
  for (let i = 0; i < EST.ROWS; i++) {
    const open = i > EST.ROWS - 300, t = new Date(Date.now() - (EST.ROWS - i) * 6e5);
    const v = { 'طابع زمني': t, 'نوع الخدمة': 'تجديد الموعد', 'الإسم رباعي': EST.TAG + ' رقم ' + i, 'رقم الهوية': '1' + String(100000000 + i), 'تاريخ الميلاد': '1990-01-01', 'رقم الجوال': 500000001,
      'العيادة': 'الباطنية', 'حالة الطلب': open ? '' : 'تم', 'رقم صف الرد الخام': 20000 + i, 'تاريخ آخر تغيير للحالة': open ? '' : t };
    rows.push(h.map(k => (v[k] === undefined ? '' : v[k])));
  }
  const at = sh.getLastRow() + 1, lack = at + rows.length - 1 - sh.getMaxRows();
  if (lack > 0) sh.insertRowsAfter(sh.getMaxRows(), lack);
  sh.getRange(at, 1, rows.length, h.length).clearDataValidations().setValues(rows);
  SpreadsheetApp.flush();
  let t = Date.now(); const a = esPreload(); console.log('preload ' + JSON.stringify(a) + ' ms ' + (Date.now() - t));
  t = Date.now(); const b = esCutover(); console.log('cutover ' + JSON.stringify(b) + ' ms ' + (Date.now() - t));
}

/* 2: الاستقبال والتكرار والانقطاع والمساعد */
function estTwo() {
  estGuard_();
  const p = PropertiesService.getScriptProperties(), ms = [];
  let refs = [];
  for (let i = 0; i < 5; i++) { const t = Date.now(); refs.push(esSubmit_(estReq_(), 'صفحة المريض').ref); ms.push(Date.now() - t); }
  console.log('submit ms ' + ms.join(',') + ' refs ' + refs.join(','));
  const k = 'est-' + Utilities.getUuid(), x = esSubmit_(estReq_(), 'المساعد الذكي', k), y = esSubmit_(estReq_(), 'المساعد الذكي', k);
  console.log('assistant retry same ref ' + (x.ref === y.ref && y.duplicate));
  let bad = ''; try { esSubmit_(estReq_({ nid: '5' }), 'x'); } catch (e) { bad = e.message; }
  console.log('bad data ' + bad);
  const url = p.getProperty('ES_GATE_URL');
  try { p.setProperty('ES_GATE_URL', url + '-off'); console.log('outage queued ' + esSubmit_(estReq_({ name: EST.TAG + ' وقت الانقطاع' }), 'صفحة المريض').queued); }
  finally { p.setProperty('ES_GATE_URL', url); }
  console.log('flush ' + JSON.stringify(esFlush()));
  const t = Date.now(), n = esCall_('byNid', { nid: estReq_().nid }).data;
  console.log('assistant reads ' + n.length + ' ms ' + (Date.now() - t));
}

/* 3: تحديث نهاية اليوم ثم الرجوع للشيت */
function estThree() {
  estGuard_();
  let t = Date.now(); console.log('nightly ' + JSON.stringify(esNightly()) + ' ms ' + (Date.now() - t));
  const sh = SpreadsheetApp.getActiveSpreadsheet().getSheetByName(EST.SHEET), h = estHead_(sh), v = sh.getDataRange().getValues();
  const mine = v.filter(r => String(r[h.indexOf('الإسم رباعي')]).indexOf(EST.TAG) === 0), st = {}, seen = {};
  let dup = 0;
  mine.forEach(r => { const s = r[h.indexOf('حالة الطلب')] || 'مفتوح', f = r[h.indexOf('رقم صف الرد الخام')]; st[s] = (st[s] || 0) + 1; if (seen[f]) dup++; seen[f] = 1; });
  console.log('sheet rows ' + mine.length + ' status ' + JSON.stringify(st) + ' duplicates ' + dup);
  t = Date.now(); console.log('rollback ' + JSON.stringify(esRollback()) + ' ms ' + (Date.now() - t) + ' on=' + esOn_());
}

/* 4: يمسح كل بيانات التجربة من نسخة الاختبار */
function estClean() {
  estGuard_();
  const ss = SpreadsheetApp.getActiveSpreadsheet(), p = PropertiesService.getScriptProperties();
  let n = 0;
  ES_TABS.concat('سجل الرسائل').forEach(name => {
    const sh = ss.getSheetByName(name); if (!sh || sh.getLastRow() < 2) return;
    const c = estHead_(sh).indexOf('الإسم رباعي'); if (c < 0) return;
    const v = sh.getRange(2, c + 1, sh.getLastRow() - 1, 1).getValues();
    for (let e = v.length - 1; e >= 0; e--) {
      if (String(v[e][0]).indexOf(EST.TAG) !== 0) continue;
      let s = e; while (s > 0 && String(v[s - 1][0]).indexOf(EST.TAG) === 0) s--;
      if (e - s + 2 >= sh.getMaxRows()) sh.insertRowAfter(sh.getMaxRows());
      sh.deleteRows(s + 2, e - s + 1); n += e - s + 1; e = s;
    }
  });
  const q = ss.getSheetByName(ES.QUEUE); if (q) ss.deleteSheet(q);
  ['EST_FIRST', 'ES_LAST_EXPORT', 'ES_DIRECT', 'ES_KEY', 'ES_GATE_URL'].forEach(k => p.deleteProperty(k));
  console.log('cleaned ' + n);
}

/* 5: المساعد على نسخة الاختبار: نفس الطلبات اللي يرسلها، بدون لمس المساعد الشغال */
function estBot() {
  estGuard_();
  const p = PropertiesService.getScriptProperties(), L = botLists_(), tag = String(Date.now()).slice(-6), wa = '9665' + '00000001';
  const data = o => Object.assign({ service: 'استعلام عن موعد', name: EST.TAG + ' للمساعد رباعي', nid: '10009' + tag.slice(1), dob: '1990-01-01', mobile: '05' + '00000001', clinic: L.clinics && L.clinics[0] || '' }, o || {});
  const ask = (k, o, x) => { const t = Date.now(), r = esBotSubmit_(Object.assign({ idempotencyKey: 'est-bot-' + tag + '-' + k, waFrom: wa, requester: { type: 'self' }, data: data(o) }, x || {})); r.ms = Date.now() - t; return r; };
  const stat = o => esBotStatus_(Object.assign({ nid: data().nid, dob: '1990-01-01', waFrom: wa }, o || {}));
  const a = ask(1); console.log('bot submit ' + JSON.stringify(a));
  console.log('bot retry ' + JSON.stringify(ask(1)));
  console.log('bot similar ' + JSON.stringify(ask(2, { notes: 'طلب ثاني' })));
  const t = Date.now(), s = stat(); console.log('bot status ' + JSON.stringify(s) + ' ms ' + (Date.now() - t));
  console.log('other mobile ' + JSON.stringify(stat({ waFrom: '9665' + '00000002' })) + ' other dob ' + JSON.stringify(stat({ dob: '1991-01-01' })));
  const url = p.getProperty('ES_GATE_URL');
  let q; try { p.setProperty('ES_GATE_URL', url + '-off'); q = ask(3, { service: 'إلغاء الموعد', clinic: L.clinics && L.clinics[1] || 'العيون', apptDate: '2027-01-10' }); } finally { p.setProperty('ES_GATE_URL', url); }
  console.log('bot outage ' + JSON.stringify(q) + ' flush ' + JSON.stringify(esFlush()));
  console.log('temp ref ' + JSON.stringify(stat({ dob: '1990', ref: q.ref }).requests.map(x => x.service + ' ' + x.status)));
  p.setProperty('EST_BOT', JSON.stringify({ nid: data().nid, ref: a.ref }));
}
function estBotAfter() { // بعد ما «يخلّص» الموظف الطلب في المنصة
  const b = JSON.parse(PropertiesService.getScriptProperties().getProperty('EST_BOT'));
  console.log('after staff ' + JSON.stringify(esBotStatus_({ nid: b.nid, dob: '1990-01-01', waFrom: '9665' + '00000001' }).requests.find(x => x.ref === b.ref)));
}
