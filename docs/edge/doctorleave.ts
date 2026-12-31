// دالة Supabase الوسيطة «doctorleave»: صفحتا «طلبات تشغيل العيادات» و«إجازات الأطباء» ← سكربت «OPD Doctors Leave Requests»
// رابط السكربت والمفتاح السري في opd_doctor_leave_link (يقرؤه مفتاح الخدمة فقط). لا يُقبل أي secret من المتصفح.
// config و list: صلاحية doctor_leaves_view أو cor_view (أو المدير). stats: تحديث أعداد التنبيه فقط، بدون بيانات في الرد.
// رد القائمة يُخزَّن 60 ثانية لأن القراءة من الشيت تأخذ ثواني.
// [2026-12-27] إدخال يدوي (mgr_*): المدير أو صاحب cor_manage فقط. يرسل للسكربت اسم المُدخل من opd_appt_members
// والحقول المسموحة فقط، والسكربت يكتب على الطلب «أدخلها الإدارة: الاسم» بنفس قواعد التعارض والمدة.
// [2026-12-31] أكواد اطلاع رؤساء الأقسام (head_list / head_reset): للمدير فقط (opd_kpi_is_admin)، ولا تُخزَّن.
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json" } });
const VIEW_ACTIONS = ["config", "list"];
const MGR_ACTIONS: Record<string, string> = {
  mgr_lookup: "doctor_lookup", mgr_check: "check", mgr_new: "submit_new",
  mgr_modify: "submit_modify", mgr_cancel: "submit_cancel", mgr_withdraw: "withdraw",
  mgr_mark_done: "mark_done", // [2026-12-27] «لم يتم» انحلت مع الطبيب ← «تم» يدوياً
};
const MGR_FIELDS = ["emp", "name", "spec", "from", "to", "mode", "targetRow"];
const HEAD_ACTIONS: Record<string, string> = { head_list: "head_list", head_reset: "head_reset" };
const PUBLIC_KEY = "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs";
const CACHE_MS = 60_000;
const cache: Record<string, { at: number; body: unknown }> = {};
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
  const asked = String(body.action ?? "");
  const stats = asked === "stats";
  const action = stats ? "list" : asked;

  const who = await sb.auth.getUser();
  if (!who.data.user?.id) return json({ ok: false, error: "not_signed_in" }, 401);
  const has = async (p: string) => (await sb.rpc("opd_has_perm", { p })).data === true; // المدير يرجع true
  const headAction = HEAD_ACTIONS[action];
  const mgrAction = MGR_ACTIONS[action] ?? headAction;
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false } });
  if (mgrAction) {
    if (headAction) {
      if ((await sb.rpc("opd_kpi_is_admin")).data !== true) return json({ ok: false, error: "not_authorized" }, 403);
    } else if (!(await has("cor_manage"))) return json({ ok: false, error: "not_authorized" }, 403);
    const me = await admin.from("opd_appt_members").select("full_name").eq("user_id", who.data.user.id).maybeSingle();
    const manager = String(me.data?.full_name ?? "").trim() || "الإدارة";
    const src = (body.req ?? {}) as Record<string, unknown>;
    const r: Record<string, unknown> = {};
    for (const k of MGR_FIELDS) if (src[k] !== undefined && src[k] !== null && src[k] !== "") r[k] = String(src[k]).slice(0, 120);
    const lk = await admin.from("opd_doctor_leave_link").select("script_url, secret").eq("id", 1).maybeSingle();
    if (!lk.data?.script_url || !lk.data?.secret) return json({ ok: false, error: "الربط مع سكربت الإجازات غير مكتمل" }, 500);
    try {
      const resp = await fetch(lk.data.script_url, {
        method: "POST",
        headers: { "Content-Type": "text/plain;charset=utf-8" },
        body: JSON.stringify({ secret: lk.data.secret, action: mgrAction, manager, req: r }),
        redirect: "follow",
        signal: AbortSignal.timeout(55000),
      });
      const text = await resp.text();
      let out: Record<string, unknown>;
      try { out = JSON.parse(text); } catch { return json({ ok: false, error: "رد غير متوقع من سكربت الإجازات (" + resp.status + ")" }, 502); }
      if (out?.ok && !headAction && mgrAction !== "check" && mgrAction !== "doctor_lookup") delete cache["list"];
      return json(out);
    } catch (e) {
      return json({ ok: false, error: "تعذر الوصول لسكربت الإجازات: " + String((e as Error)?.message ?? e) }, 502);
    }
  }
  const view = (await has("cor_view")) || (!stats && (await has("doctor_leaves_view")));
  if (!view || !VIEW_ACTIONS.includes(action)) return json({ ok: false, error: "not_authorized" }, 403);

  if (stats && (await admin.rpc("opd_cor_claim")).data !== true) return json({ ok: true, fresh: true });

  const fresh = body.refresh === true || stats;
  const hit = cache[action];
  if (!fresh && hit && Date.now() - hit.at < CACHE_MS) return json(hit.body);

  const link = await admin.from("opd_doctor_leave_link").select("script_url, secret").eq("id", 1).maybeSingle();
  const url = link.data?.script_url, secret = link.data?.secret;
  if (!url || !secret) return json({ ok: false, error: "الربط مع سكربت الإجازات غير مكتمل" }, 500);
  try {
    const r = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "text/plain;charset=utf-8" },
      body: JSON.stringify({ secret, action }), // بدون أي معاملات من المتصفح
      redirect: "follow",
      signal: AbortSignal.timeout(55000),
    });
    const text = await r.text();
    let out: Record<string, unknown>;
    try { out = JSON.parse(text); } catch { return json({ ok: false, error: "رد غير متوقع من سكربت الإجازات (" + r.status + ")" }, 502); }
    if (out && out.ok) {
      cache[action] = { at: Date.now(), body: out };
      if (action === "list" && Array.isArray(out.items)) {
        const items = out.items as Array<{ row?: number; status?: string }>;
        const put = await admin.rpc("opd_cor_put", {
          p_leaves: items.length,
          p_appts: items.filter((x) => x.status === "APPTS" || x.status === "NOT_DONE").length,
          p_max_row: items.reduce((m, x) => Math.max(m, Number(x.row) || 0), 0),
        });
        if (put.error) console.error("cor stats:", put.error.message);
      }
    }
    return json(stats ? { ok: out?.ok === true } : out);
  } catch (e) {
    return json({ ok: false, error: "تعذر الوصول لسكربت الإجازات: " + String((e as Error)?.message ?? e) }, 502);
  }
});
