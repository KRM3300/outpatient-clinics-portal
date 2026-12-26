// دالة Supabase «kpistats»: أعداد لوحة المؤشرات المباشرة لفترة (10 ديسمبر 2026).
// - من يشوف لوحة المؤشرات (المدير أو صاحب صلاحية الاطلاع) فقط.
// - الشيتات: إجراء «kpiAll» في سكربت OPD Services Responses (KpiStats.gs) بنفس ربط «eservices» (opd_eservices_link).
// - المنصة: opd_kpi_live (تجربة المريض وعدم الالتزام) بصلاحية المستخدم نفسه.
// - أعداد فقط، بدون بيانات مرضى.
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json" } });
const PUBLIC_KEY = "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs";
function serviceKey(): string {
  try {
    const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    const k = keys.default ?? Object.values(keys)[0];
    if (k) return String(k);
  } catch { /* تجاهل */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}
const iso = (s: unknown) => (/^\d{4}-\d{2}-\d{2}$/.test(String(s ?? "")) ? String(s) : "");

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const auth = req.headers.get("Authorization") ?? "";
    const url = Deno.env.get("SUPABASE_URL")!;
    const user = createClient(url, PUBLIC_KEY, { global: { headers: { Authorization: auth } }, auth: { persistSession: false } });
    const { data: u } = await user.auth.getUser();
    if (!u?.user) return json({ ok: false, error: "سجّل دخولك" }, 401);
    const [adm, view] = await Promise.all([user.rpc("opd_kpi_is_admin"), user.rpc("opd_kpi_can_view")]);
    if (adm.data !== true && view.data !== true) return json({ ok: false, error: "لا توجد صلاحية" }, 403);

    let body: Record<string, unknown> = {};
    try { body = await req.json(); } catch { /* فاضي */ }
    const from = iso(body.from), to = iso(body.to);
    if (!from || !to || to < from) return json({ ok: false, error: "الفترة غير صحيحة" }, 400);

    const admin = createClient(url, serviceKey(), { auth: { persistSession: false } });
    const sheets = (async () => {
      const link = await admin.from("opd_eservices_link").select("script_url, secret").eq("id", 1).maybeSingle();
      const su = link.data?.script_url, secret = link.data?.secret;
      if (!su || !secret) return { error: "الربط مع سكربت الشيت غير مكتمل" };
      try {
        const r = await fetch(su, {
          method: "POST", headers: { "Content-Type": "text/plain;charset=utf-8" },
          body: JSON.stringify({ action: "kpiAll", from, to, secret }), redirect: "follow", signal: AbortSignal.timeout(140000),
        });
        const t = await r.text();
        const j = JSON.parse(t);
        if (j.ok) {
          // [الحفظ المباشر] أرقام الخدمات الإلكترونية وسجل الرسائل من المنصة، والباقي من الشيتات كما هو
          const st = await admin.from("opd_es_settings").select("live").eq("id", 1).maybeSingle();
          if (st.error) {
            j.data.esvc = { error: "تعذر قراءة أرقام الخدمات الإلكترونية" }; j.data.esvcX = j.data.esvc;
          } else if (st.data?.live === true) {
            const x = await admin.rpc("opd_es_stats", { p_from: from, p_to: to });
            const bad = { error: "تعذر حساب أرقام الخدمات الإلكترونية" };
            j.data.esvc = x.error ? bad : { ...x.data.esvc, employees: undefined };
            j.data.esvcX = x.error ? bad : x.data.esvcX;
          }
        }
        return j.ok ? j.data : { error: j.error || "خطأ من سكربت الشيت" };
      } catch (e) { return { error: "تعذر الوصول لسكربت الشيت: " + String((e as Error).message || e) }; }
    })();
    const live = user.rpc("opd_kpi_live", { p_from: from, p_to: to });
    const [s, l] = await Promise.all([sheets, live]);
    return json({ ok: true, data: { from, to, sheets: s, live: l.error ? { error: l.error.message } : l.data } });
  } catch (e) {
    return json({ ok: false, error: String((e as Error).message || e) }, 500);
  }
});
