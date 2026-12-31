// نسخة من الإضافة في Code.gs بمشروع «OPD Doctors Leave Requests» (النشر 23، 31 ديسمبر 2026). بدون أسرار.
// وفي mgrRun_ بعد req.__mgr = mgr: head_list ← headAdminList_() ، head_reset ← headAdminReset_(req.spec, mgr)

/* ======================= [2026-12-31] اطلاع رئيس القسم على إجازات قسمه =======================
 * كود اطلاع لكل تخصص (غير كود الموافقة): مبدئي عشوائي يعطيه المدير لرئيس القسم، وأول دخول يجبره يغيّره.
 * الكود الخاص يُحفظ مشفّراً (SHA-256 مع ملح) في خاصية HEAD_VIEW، فلا يراه أحد. للقراءة فقط: لا تقديم ولا تعديل.
 * المدير من المنصة (عبر doctorleave، للمدير فقط): head_list يعرض المبدئي وحالة كل قسم، head_reset يرجّع القسم لكود مبدئي جديد.
 */
function headStore_() {
  const p = PropertiesService.getScriptProperties();
  let o = {};
  try { o = JSON.parse(p.getProperty('HEAD_VIEW') || '{}') || {}; } catch (e) { o = {}; }
  let ch = false;
  DL.SPECIALTIES.forEach(s => { if (!o[s] || !o[s].d) { o[s] = { d: headGen_(), h: '', c: '', l: '' }; ch = true; } });
  if (ch) p.setProperty('HEAD_VIEW', JSON.stringify(o));
  return o;
}
function headSave_(o) { PropertiesService.getScriptProperties().setProperty('HEAD_VIEW', JSON.stringify(o)); }
function headGen_() {
  const a = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const b = Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, Utilities.getUuid() + Date.now());
  let s = '';
  for (let i = 0; i < 8; i++) s += a[(b[i] + 256) % a.length];
  return s.slice(0, 4) + '-' + s.slice(4);
}
function headSalt_() {
  const p = PropertiesService.getScriptProperties();
  let s = p.getProperty('HEAD_SALT');
  if (!s) { s = Utilities.getUuid(); p.setProperty('HEAD_SALT', s); }
  return s;
}
function headNorm_(c) { return cleanCode_(c).toUpperCase().replace(/[\s-]+/g, ''); }
function headHash_(n) {
  return Utilities.base64Encode(Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, headSalt_() + '|' + n, Utilities.Charset.UTF_8));
}
function headFind_(o, code) {
  const n = headNorm_(code);
  if (n.length < 6) return null;
  const h = headHash_(n);
  for (const s in o) {
    const x = o[s];
    if (x.h ? x.h === h : headNorm_(x.d) === n) return { spec: s, def: !x.h };
  }
  return null;
}
function headNow_() { return Utilities.formatDate(new Date(), DL.TZ, 'yyyy/MM/dd HH:mm'); }
function headGuard_(fn) {
  const c = CacheService.getScriptCache(), k = 'dl_head_fail';
  const f = Number(c.get(k) || 0);
  if (f >= 10) return err_('LOCKED');
  const r = fn();
  if (r && r.error === 'HEAD_BAD') c.put(k, String(f + 1), 900);
  return r;
}
function headList_(spec) {
  const t = today_(), key = String(spec).trim().toLowerCase();
  const alias = { 'التجميل - plastic': 'جراحة التجميل - plastic surgery' }; // تسمية قديمة في الشيت لنفس القسم
  const items = readRows_(true).filter(r => { const s = String(r.spec).trim().toLowerCase(); return (alias[s] || s) === key; })
    .map(r => { if (r.status === 'PENDING' && r.to < t) r.status = 'NO_STATUS'; return r; })
    .sort((a, b) => b.from - a.from || b.row - a.row)
    .map(r => { const x = cardLite_(r); x.name = r.name; x.current = r.to >= t; delete x.row; return x; });
  return { ok: true, spec: spec, today: fmt_(t), items: items };
}

/** دخول رئيس القسم: الكود المبدئي يطلب التغيير، والخاص يرجّع إجازات القسم */
function headLogin(code) {
  try {
    return headGuard_(() => withLock_(() => {
      const o = headStore_();
      const m = headFind_(o, code);
      if (!m) return err_('HEAD_BAD');
      if (m.def) return { ok: true, mustChange: true, spec: m.spec };
      o[m.spec].l = headNow_(); headSave_(o);
      return headList_(m.spec);
    }));
  } catch (e) { return fail_(e); }
}

/** تغيير كود الاطلاع (أول دخول أو أي وقت): يتطلب الكود الحالي */
function headSetCode(oldCode, newCode) {
  try {
    return headGuard_(() => withLock_(() => {
      const o = headStore_();
      const m = headFind_(o, oldCode);
      if (!m) return err_('HEAD_BAD');
      const n = headNorm_(newCode);
      if (n.length < 6 || n.length > 30) return err_('HEAD_SHORT');
      if (n === headNorm_(o[m.spec].d) || n === headNorm_(oldCode)) return err_('HEAD_SAME');
      const other = headFind_(o, n);
      if (other && other.spec !== m.spec) return err_('HEAD_TAKEN');
      o[m.spec].h = headHash_(n); o[m.spec].c = headNow_(); o[m.spec].l = headNow_();
      headSave_(o);
      const r = headList_(m.spec); r.changed = true; return r;
    }));
  } catch (e) { return fail_(e); }
}

/** للمدير من المنصة فقط (doctorleave يتحقق أنه المدير) */
function headAdminList_() {
  const o = headStore_();
  return { ok: true, items: DL.SPECIALTIES.map(s => ({ spec: s, code: o[s].h ? '' : o[s].d, changed: !!o[s].h,
    changedAt: o[s].c || '', lastIn: o[s].l || '', resetAt: o[s].r || '' })) };
}
function headAdminReset_(spec, mgr) {
  return withLock_(() => {
    const o = headStore_();
    if (!o[spec]) return err_('TARGET');
    o[spec] = { d: headGen_(), h: '', c: '', l: o[spec].l || '', r: headNow_() + ' · ' + mgr };
    headSave_(o);
    return headAdminList_();
  });
}
/** فحص يدوي من المحرر: التخصصات المكتوبة في الشيت ومطابقتها لقائمة الأقسام (XX = ما تطابق) */
function headSpecAudit() {
  const set = {};
  readRows_(true).forEach(r => { set[r.spec] = (set[r.spec] || 0) + 1; });
  const out = Object.keys(set).map(k => (DL.SPECIALTIES.indexOf(k) >= 0 ? 'OK ' : 'XX ') + k + ' : ' + set[k]);
  Logger.log(out.join('\n'));
  return out;
}
