// دالة Supabase الوسيطة «pebook»: صفحة «حجز موعد إضافي» ← سكربت شيت OPD Services Responses (قسم الحجز الإضافي في OpsCoord.gs)
// نفس ربط «eservices» (رابط السكربت والمفتاح السري في opd_eservices_link).
// - الصلاحية pe_book (أو المدير): حجز، الحجوزات، سجل رسائل تجربة المريض، المؤشرات.
// - بيانات المرضى تبقى في شيت «حجز موعد إضافي – تجربة المريض» ولا تُخزَّن في Supabase. سجل التدقيق: رقم الحجز فقط.
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json" } });
const ACTIONS = ["pbMe", "pbSave", "pbList", "pbMsgs", "pbSent", "pbFail", "pbStats"];
const PUBLIC_KEY = "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs";
function serviceKey(): string {
  try {
    const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    const k = keys.default ?? Object.values(keys)[0];
    if (k) return String(k);
  } catch { /* تجاهل */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}

async function script(payload: Record<string, unknown>) {
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false } });
  const link = await admin.from("opd_eservices_link").select("script_url, secret").eq("id", 1).maybeSingle();
  const url = link.data?.script_url, secret = link.data?.secret;
  if (!url || !secret) return { ok: false, error: "الربط مع سكربت الشيت غير مكتمل" };
  const r = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "text/plain;charset=utf-8" },
    body: JSON.stringify({ ...payload, secret }),
    redirect: "follow",
    signal: AbortSignal.timeout(55000),
  });
  const text = await r.text();
  try { return JSON.parse(text); } catch { return { ok: false, error: "رد غير متوقع من سكربت الشيت (" + r.status + ")" }; }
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

  const [book, isAdmin] = await Promise.all([
    sb.rpc("opd_has_perm", { p: "pe_book" }).then((r) => r.data === true),
    sb.rpc("opd_kpi_is_admin").then((r) => r.data === true),
  ]);
  if (!isAdmin && !book) return json({ ok: false, error: "not_authorized" }, 403);

  const who = await sb.auth.getUser();
  if (!who.data.user?.id) return json({ ok: false, error: "not_signed_in" }, 401);
  const mem = await sb.rpc("opd_my_full_name");
  const actor = String(mem.data ?? "").trim() || String(who.data.user?.email ?? "");
  if (action === "pbMe") return json({ ok: true, data: { admin: isAdmin, name: actor } });

  try {
    const out = await script({ action, data: body.data, q: body.q, ref: body.ref, from: body.from, to: body.to, actor, admin: isAdmin });
    if (out && out.ok && out.data && (action === "pbSave" || action === "pbSent")) {
      await sb.rpc("opd_pebook_audit", { p_action: action === "pbSave" ? "pb_book" : "pb_sent", p_ref: String(out.data.ref ?? "") });
    }
    return json(out);
  } catch (e) {
    return json({ ok: false, error: "تعذر الوصول لسكربت الشيت: " + String((e as Error)?.message ?? e) }, 502);
  }
});
