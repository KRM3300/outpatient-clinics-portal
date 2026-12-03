// دالة Supabase الوسيطة «overdue»: «مواعيد تحتاج حجز» في صفحة المهام ← سكربت شيت OPD Services Responses (قسم المواعيد في OpsCoord.gs)
// نفس ربط «eservices» (رابط السكربت والمفتاح السري في opd_eservices_link).
// - overdue_book: يشوف الحالات وينفّذ (تم التقديم / تعذر) · overdue_supervise: يشوف الكل + الأعداد · المدير: الكل + الاستيراد
// - بيانات المرضى تبقى في شيت «مواعيد تحتاج حجز» ولا تُخزَّن في Supabase. سجل التدقيق: أعداد الاستيراد ورقم الموعد فقط.
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json" } });
const ACTIONS = ["ovdMe", "ovdImport", "ovdList", "ovdCounts", "ovdDone", "ovdFail"];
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
  const [book, sup, isAdmin] = await Promise.all([
    has("overdue_book"), has("overdue_supervise"), sb.rpc("opd_kpi_is_admin").then((r) => r.data === true),
  ]);
  if (!isAdmin && !book && !sup) return json({ ok: false, error: "not_authorized" }, 403);
  if (action === "ovdImport" && !isAdmin) return json({ ok: false, error: "not_authorized" }, 403);
  if ((action === "ovdDone" || action === "ovdFail") && !isAdmin && !book && !sup) return json({ ok: false, error: "not_authorized" }, 403);

  const who = await sb.auth.getUser();
  if (!who.data.user?.id) return json({ ok: false, error: "not_signed_in" }, 401);
  const mem = await sb.rpc("opd_my_full_name");
  const actor = String(mem.data ?? "").trim() || String(who.data.user?.email ?? "");
  if (action === "ovdMe") return json({ ok: true, data: { book: book || isAdmin, supervise: sup || isAdmin, admin: isAdmin, name: actor } });

  const admin = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false } });
  const link = await admin.from("opd_eservices_link").select("script_url, secret").eq("id", 1).maybeSingle();
  const url = link.data?.script_url, secret = link.data?.secret;
  if (!url || !secret) return json({ ok: false, error: "الربط مع سكربت الشيت غير مكتمل" }, 500);

  try {
    const r = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "text/plain;charset=utf-8" },
      body: JSON.stringify({ action, file: body.file, mid: body.mid, new_appt: body.new_appt, reason: body.reason, actor, admin: isAdmin, secret }),
      redirect: "follow",
      signal: AbortSignal.timeout(55000),
    });
    const text = await r.text();
    let out: { ok?: boolean; data?: Record<string, unknown>; error?: string };
    try { out = JSON.parse(text); }
    catch { return json({ ok: false, error: "رد غير متوقع من سكربت الشيت (" + r.status + ")" }, 502); }
    if (out && out.ok && out.data && (action === "ovdImport" || action === "ovdDone" || action === "ovdFail")) {
      const d = out.data;
      await sb.rpc("opd_overdue_audit", {
        p_action: action === "ovdImport" ? "overdue_import" : action === "ovdDone" ? "overdue_done" : "overdue_fail",
        p_detail: action === "ovdImport" ? { added: d.added, updated: d.updated, closed: d.closed, date: d.date } : { mid: String(body.mid ?? "") },
      });
    }
    return json(out);
  } catch (e) {
    return json({ ok: false, error: "تعذر الوصول لسكربت الشيت: " + String((e as Error)?.message ?? e) }, 502);
  }
});
