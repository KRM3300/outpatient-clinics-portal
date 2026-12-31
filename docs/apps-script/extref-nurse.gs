/**
 * طلبات التحويل الخارجي للتمريض (صفحة الجوال) — مشروع Apps Script مستقل في حساب جوجل العيادات.
 * الصفحة نفسها (Index.html) تتصل بالمنصة مباشرة (Supabase) بالمفتاح العام، والرمز يتحقق منه الخادم.
 * هذا الملف يقدّم الصفحة فقط، ويؤرشف خطابات الرفض لدرايف العيادات بعد شهر:
 *   - archiveLetters() يومياً: يطلب من دالة الحافة extref-nurse الخطابات المستحقة بتوكن هوية جوجل
 *     (ScriptApp.getIdentityToken، بدون أي مفتاح سري محفوظ)، يحفظها في مجلد الدرايف، ثم يبلغ الدالة فتحذفها من المنصة.
 *   - setupArchive() مرة واحدة: ينشئ المجلد والمشغل اليومي.
 * النشر: Deploy → Web app → Execute as: Me، Who has access: Anyone.
 */
const XR = Object.freeze({
  EDGE: 'https://omugonzzrulsdpnycact.supabase.co/functions/v1/extref-nurse',
  FOLDER: 'OPD · خطابات رفض التحويل الخارجي (أرشيف)',
  ZONE: 'Asia/Riyadh'
});

function doGet() {
  return HtmlService.createTemplateFromFile('Index').evaluate()
    .setTitle('طلبات التحويل الخارجي · التمريض')
    .addMetaTag('viewport', 'width=device-width, initial-scale=1')
    .setXFrameOptionsMode(HtmlService.XFrameOptionsMode.DEFAULT);
}

function folder_() {
  const it = DriveApp.getFoldersByName(XR.FOLDER);
  return it.hasNext() ? it.next() : DriveApp.createFolder(XR.FOLDER);
}

function setupArchive() {
  folder_();
  ScriptApp.getProjectTriggers().filter(t => t.getHandlerFunction() === 'archiveLetters').forEach(t => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger('archiveLetters').timeBased().atHour(2).everyDays(1).inTimezone(XR.ZONE).create();
  Logger.log('تم إعداد أرشفة خطابات الرفض يومياً بين 2 و3 فجراً.');
}

function edge_(body) {
  body.id_token = ScriptApp.getIdentityToken();
  const r = UrlFetchApp.fetch(XR.EDGE, { method: 'post', contentType: 'application/json', payload: JSON.stringify(body), muteHttpExceptions: true });
  const j = JSON.parse(r.getContentText() || '{}');
  if (r.getResponseCode() !== 200 || j.error) throw new Error('extref-nurse: ' + r.getResponseCode() + ' ' + (j.error || ''));
  return j;
}

function archiveLetters() {
  const dir = folder_();
  for (let round = 0; round < 5; round++) {
    const got = edge_({ action: 'archive_pull' });
    const items = got.items || [];
    if (!items.length) return;
    const done = [];
    items.forEach(it => {
      const ext = (String(it.name || '').match(/\.[A-Za-z0-9]{2,5}$/) || [it.mime === 'application/pdf' ? '.pdf' : '.jpg'])[0];
      const nm = ['طلب', it.id, it.file_no || '', String(it.patient || '').slice(0, 40), it.ref_date || ''].join(' - ').replace(/[\\/:*?"<>|]/g, ' ') + ext;
      const f = dir.createFile(Utilities.newBlob(Utilities.base64Decode(it.b64), it.mime || 'application/pdf', nm));
      done.push({ id: it.id, drive_id: f.getId() });
    });
    edge_({ action: 'archive_done', items: done });
    if (items.length < 10) return;
  }
}
