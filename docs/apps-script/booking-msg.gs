/*******************************************************
 * نقص بيانات طلبات الحجز الموحّدة ← «سجل الرسائل» — ملف BookingMsg.gs في سكربت شيت «OPD Services Responses» (20 ديسمبر 2026)
 * إضافة فقط. الاستدعاء من دالة Supabase «bookingmsg» (الإجراء bkMsg)، والتوجيه في doPost: أي إجراء يبدأ بـ bk.
 * المفتاح: «طلبات الحجز#BK#رقم الطلب». نفس الطلب ونفس الملاحظة ما تتكرر ما دامت رسالتها ما انرسلت.
 ********************************************************/
function bkPortal_(req) {
  try {
    if (req.action === 'bkMsg') return { ok: true, data: bkMsg_(req) };
    return { ok: false, error: 'unknown_action' };
  } catch (err) {
    console.log('bk ' + req.action + ': ' + (err && err.stack || err));
    return { ok: false, error: String(err && err.message || err) };
  }
}

function bkMsg_(req) {
  const id = String(req.id || ''), name = opsClean_(req.name, 120), clinic = opsClean_(req.clinic, 80), note = opsClean_(req.note, 500);
  const mobile = opsMobile_(req.mobile);
  if (!/^[0-9a-f-]{36}$/.test(id)) throw new Error('رقم الطلب غير صحيح');
  if (!/^05\d{8}$/.test(mobile)) throw new Error('رقم الجوال غير صحيح');
  if (!name || !note || [name, clinic, note].some(s => s.charAt(0) === '=')) throw new Error('بيانات الرسالة ناقصة');
  const key = 'طلبات الحجز#BK#' + id;
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(25000)) throw new Error('الشيت مشغول، حاول بعد لحظات');
  try {
    const sh = SpreadsheetApp.getActiveSpreadsheet().getSheetByName(OPD.SHEET_MESSAGES);
    if (!sh) throw new Error('سجل الرسائل غير موجود');
    const h = getHeaders_(sh), c = n => getHeaderCol_(h, n);
    const kC = c(OPD.TECH_MESSAGE_KEY), sC = c('حالة الرسالة'), nC = findColTrim_(h, 'ملاحظات موظف الاستقبال');
    if (!kC || !sC || !nC) throw new Error('أعمدة سجل الرسائل غير متوقعة');
    const last = sh.getLastRow(), start = Math.max(2, last - 1499);
    if (last >= 2) {
      const rows = sh.getRange(start, 1, last - start + 1, h.length).getValues();
      const dup = rows.some(r => String(r[kC - 1]) === key && String(r[sC - 1]).trim() !== 'تم' && String(r[nC - 1]).trim() === note);
      if (dup) return { added: false };
    }
    const row = new Array(h.length).fill(''), now = new Date();
    const put = (n, v) => { const x = findColTrim_(h, n); if (x) row[x - 1] = v; };
    put('تاريخ النسخ إلى سجل الرسائل', now); put('طابع زمني', now); put('الإسم رباعي', name); put('رقم الجوال', mobile.slice(1));
    put('العيادة', clinic); row[nC - 1] = note; row[kC - 1] = key;
    sh.getRange(last + 1, 1, 1, h.length).setValues([row]);
  } finally { lock.releaseLock(); }
  CacheService.getScriptCache().remove(PORTAL_API.CACHE_LIST);
  return { added: true };
}
