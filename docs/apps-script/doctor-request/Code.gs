/**
 * [2027-01-01] الرابط الموحد لطلبات الحجز من الممارسين (أطباء وتمريض) — سكربت قوقل مستقل في حساب العيادات.
 * الصفحة Index.html بنفس شكل صفحة الخدمات الإلكترونية للمرضى، وكل طلب يذهب مباشرة لمنصة العيادات الخارجية
 * (الحجوزات الموحدة) عبر الدالة opd_dr_req_submit. لا يُكتب أي شيء في شيت، ولا يحتوي السكربت أي رمز دخول:
 * التحقق من رمز كل نوع والبيانات يتم في المنصة.
 * المشروع: «طلب حجز موعد للممارسين (الرابط الموحد)» في حساب alrass.opd1، الرابط:
 *   https://script.google.com/macros/s/AKfycbz6_LITw4BoCQZApBNaFAStItAKA3_7mCdRy6L2uTD89iz6WQvQM0Q5rFapfQ0LhwNOFw/exec
 * النشر: Deploy ← New deployment ← Web app ← Execute as: Me ← Who has access: Anyone.
 */
const DR = Object.freeze({
  RPC: 'https://omugonzzrulsdpnycact.supabase.co/rest/v1/rpc/',
  KEY: 'sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs', // مفتاح عام (publishable) مثل صفحات المنصة
});

function doGet() {
  return HtmlService.createHtmlOutputFromFile('Index')
    .setTitle('طلب حجز موعد للممارسين | مستشفى الرس العام')
    .addMetaTag('viewport', 'width=device-width, initial-scale=1, viewport-fit=cover');
}

function drRpc_(fn, body) {
  const res = UrlFetchApp.fetch(DR.RPC + fn, {
    method: 'post', contentType: 'application/json', muteHttpExceptions: true,
    headers: { apikey: DR.KEY, Authorization: 'Bearer ' + DR.KEY },
    payload: JSON.stringify(body || {}),
  });
  const txt = res.getContentText();
  let j = null; try { j = JSON.parse(txt); } catch (e) {}
  if (res.getResponseCode() >= 300) return { ok: false, error: (j && (j.message || j.hint)) || ('HTTP ' + res.getResponseCode()) };
  return { ok: true, data: j };
}

function getRoutes() {
  const r = drRpc_('opd_dr_req_routes', {});
  return r.ok && r.data ? r.data : { emergency: false, phc_triage: false };
}

function submitRequest(p) {
  if (!p || typeof p !== 'object') return { ok: false, error: 'KIND' };
  const r = drRpc_('opd_dr_req_submit', { p: p });
  if (!r.ok) return { ok: false, error: String(r.error) };
  return r.data;
}
