// دالة Supabase الوسيطة «opscoord»: قسم «تنسيق العمليات» في المنصة ← سكربت شيت OPD Services Responses (OpsCoord.gs)
// نفس ربط «eservices» (رابط السكربت والمفتاح السري في opd_eservices_link)، لكن بصلاحيات تنسيق العمليات:
// - ops_handle أو ops_supervisor: الطلبات وسجل الرسائل والبحث والإحصائية
// - ops_supervisor: تعديل الملاحظات الجاهزة
// - prod_view أو مشاهد المؤشرات: الإحصائية فقط (لصفحتي الإنتاجية والمؤشرات)
// - برنامج الخلوع الولادية (ddh*): prog_register أو ops_handle أو ops_supervisor (9 ديسمبر 2026)
// - تعديل بيانات مريض الخلوع وحذفه (ddhEdit / ddhDelete): ops_handle أو ops_supervisor فقط (15 ديسمبر 2026)
// - إضافة مريض لقائمة الخلوع من طلبه في حجز البرامج (ddhAdd): ops_handle أو ops_supervisor فقط (17 ديسمبر 2026)
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json" } });
const ACTIONS = ["opsList", "opsUpdate", "opsMsg", "opsSearch", "opsStats", "opsNotesSave", "ddhList", "ddhCheck", "ddhRegister", "ddhCase", "ddhEdit", "ddhDelete", "ddhAdd"];
const PUBLIC_KEY = "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs";
function serviceKey(): string {
  try {
    const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    const k = keys.default ?? Object.values(keys)[0];
    if (k) return String(k);
  } catch { /* تجاهل */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ ok: false, error: "method" }, 405);
  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return json({ ok: false, error: "not_signed_in" }, 401);

  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY") ?? PUBLIC_KEY, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false },
  });
  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { body = {}; }
  const action = String(body.action);
  if (!ACTIONS.includes(action)) return json({ ok: false, error: "unknown_action" }, 400);

  const has = async (p: string) => (await sb.rpc("opd_has_perm", { p })).data === true;
  const [handle, sup] = await Promise.all([has("ops_handle"), has("ops_supervisor")]);
  const staff = handle || sup;
  const ddh = action.startsWith("ddh");
  let statsOnly = false;
  if (ddh) {
    if (!staff && !(await has("prog_register"))) return json({ ok: false, error: "not_authorized" }, 403);
  } else if (!staff) {
    if (action !== "opsStats") return json({ ok: false, error: "not_authorized" }, 403);
    const [prod, kpi] = await Promise.all([has("prod_view"), sb.rpc("opd_kpi_can_view").then((r) => r.data === true)]);
    if (!prod && !kpi) return json({ ok: false, error: "not_authorized" }, 403);
    statsOnly = !prod; // مشاهد المؤشرات بدون صلاحية الإنتاجية: بدون أسماء الموظفين
  }
  if ((action === "ddhEdit" || action === "ddhDelete") && !staff) {
    return json({ ok: false, error: "تعديل بيانات المريض وحذفه لمنسق العمليات فقط" }, 403);
  }
  if (action === "ddhAdd" && !staff) return json({ ok: false, error: "الإضافة من طلبات البرامج لمنسق العمليات فقط" }, 403);
  if (action === "opsNotesSave" && !sup) return json({ ok: false, error: "تعديل الملاحظات لمشرف تنسيق العمليات فقط" }, 403);

  const who = await sb.auth.getUser();
  const uid = who.data.user?.id;
  if (!uid) return json({ ok: false, error: "not_signed_in" }, 401);
  const mem = await sb.rpc("opd_my_full_name");
  const actor = String(mem.data ?? "").trim() || String(who.data.user?.email ?? "");
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false } });
  const link = await admin.from("opd_eservices_link").select("script_url, secret").eq("id", 1).maybeSingle();
  const url = link.data?.script_url, secret = link.data?.secret;
  if (!url || !secret) return json({ ok: false, error: "الربط مع سكربت الشيت غير مكتمل" }, 500);

  try {
    const r = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "text/plain;charset=utf-8" },
      body: JSON.stringify({ ...body, action, actor, employee: undefined, secret }),
      redirect: "follow",
      signal: AbortSignal.timeout(55000),
    });
    const text = await r.text();
    let out: { ok?: boolean; data?: Record<string, unknown>; error?: string };
    try { out = JSON.parse(text); }
    catch { return json({ ok: false, error: "رد غير متوقع من سكربت الشيت (" + r.status + ")" }, 502); }
    if (out && out.ok && out.data) {
      out.data.sup = sup;
      if (ddh) out.data.canEdit = staff;
      if (ddh && !staff) delete out.data.outside; // طلبات المرضى خارج القائمة للمنسق فقط
      if (statsOnly) delete out.data.employees;
    }
    return json(out);
  } catch (e) {
    return json({ ok: false, error: "تعذر الوصول لسكربت الشيت: " + String((e as Error)?.message ?? e) }, 502);
  }
});
