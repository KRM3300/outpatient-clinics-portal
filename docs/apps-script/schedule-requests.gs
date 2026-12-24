/*******************************************************
 * طلبات فتح وتعديل جدول العيادة — مستقلة عن طلبات الإجازات
 * يتحقق من كود رئيس القسم ويعطي الصفحة رمز دخول مؤقتاً (ساعتان) موقّعاً بمفتاح المنصة.
 * الطلب نفسه يُحفظ في منصة العيادات الخارجية، ولا يُكتب شيء في شيت الإجازات.
 *
 * Prepared by Khalid Rumayh Alrumayh
 ********************************************************/
function schedToken(emp, code) {
  try {
    emp = cleanEmp_(emp); code = cleanCode_(code);
    if (!emp) return err_('EMP');
    if (!code) return err_('CODE');
    const c = CacheService.getScriptCache(), k = 'sc_fail_' + emp, fails = Number(c.get(k) || 0);
    if (fails >= 8) return err_('LOCKED');
    if (!schedCodeOk_(emp, code)) { c.put(k, String(fails + 1), 900); return err_('SC_CODE'); }
    const key = PropertiesService.getScriptProperties().getProperty('PORTAL_SECRET');
    if (!key) return err_('SERVER');
    const exp = Math.floor(Date.now() / 1000) + 7200;
    const sig = Utilities.computeHmacSha256Signature('sched|' + emp + '|' + exp, key)
      .map(b => ((b + 256) % 256).toString(16).padStart(2, '0')).join('');
    return { ok: true, token: emp + '.' + exp + '.' + sig };
  } catch (e) { return fail_(e); }
}

/** الكود مقبول إذا كان من قائمة HEAD_CODES، أو مستخدماً في طلب سابق للطبيب، أو لطبيبين غيره في نفس التخصص.
 *  الطبيب الجديد (بدون أي طلب سابق): يكفي أن الكود مستخدم لطبيبين غيره */
function schedCodeOk_(emp, code) {
  const dept = DL.DEPT_CODES[code];
  if (!dept && PropertiesService.getScriptProperties().getProperty('HEAD_CODES')) return headCodeAllowed_(code);
  const rows = readRows_(), own = rows.filter(r => r.emp === emp);
  if (dept) return !own.length || own[own.length - 1].spec === dept; // كود قسم واحد (DL.DEPT_CODES)
  if (own.some(r => sameCode_(r.code, code))) return true;
  const spec = own.length ? own[own.length - 1].spec : '';
  const others = {};
  rows.forEach(r => { if (r.emp !== emp && (!spec || r.spec === spec) && sameCode_(r.code, code)) others[r.emp] = 1; });
  return Object.keys(others).length >= 2;
}

/** اختبار داخلي: يتأكد من قبول كود صحيح ورفض كود خاطئ، ولا يطبع أي كود */
function testSched() {
  const r = readRows_().filter(x => x.code).pop(), a = schedToken(r.emp, r.code), p = String(a.token || '').split('.');
  console.log(JSON.stringify({ ok: a.ok, emp: p[0], exp: p[1], sig: String(p[2] || '').slice(0, 10), len: String(p[2] || '').length, wrong: schedToken('100001', 'x-' + Date.now()).error }));
}
