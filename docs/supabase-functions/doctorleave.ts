// دالة Supabase الوسيطة «doctorleave»: صفحة «إجازات الأطباء» في المنصة ← سكربت «OPD Doctors Leave Requests» (18 ديسمبر 2026)
// رابط السكربت والمفتاح السري في opd_doctor_leave_link (يقرؤه مفتاح الخدمة فقط). لا يُقبل أي secret من المتصفح.
// المرحلة 1: صلاحية doctor_leaves_view (أو المدير) ← config و list فقط. أي أمر غيرها يُرفض not_authorized.
// رد القائمة يُخزَّن 60 ثانية لأن القراءة من الشيت تأخذ ثواني.
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json" } });
const VIEW_ACTIONS = ["config", "list"];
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
  const action = String(body.action ?? "");

  const who = await sb.auth.getUser();
  if (!who.data.user?.id) return json({ ok: false, error: "not_signed_in" }, 401);
  const view = (await sb.rpc("opd_has_perm", { p: "doctor_leaves_view" })).data === true; // المدير يرجع true
  if (!view || !VIEW_ACTIONS.includes(action)) return json({ ok: false, error: "not_authorized" }, 403);

  const fresh = body.refresh === true;
  const hit = cache[action];
  if (!fresh && hit && Date.now() - hit.at < CACHE_MS) return json(hit.body);

  const admin = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false } });
  const link = await admin.from("opd_doctor_leave_link").select("script_url, secret").eq("id", 1).maybeSingle();
  const url = link.data?.script_url, secret = link.data?.secret;
  if (!url || !secret) return json({ ok: false, error: "الربط مع سكربت الإجازات غير مكتمل" }, 500);
  try {
    const r = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "text/plain;charset=utf-8" },
      body: JSON.stringify({ secret, action }), // المرحلة 1: بدون أي معاملات من المتصفح
      redirect: "follow",
      signal: AbortSignal.timeout(55000),
    });
    const text = await r.text();
    let out: Record<string, unknown>;
    try { out = JSON.parse(text); } catch { return json({ ok: false, error: "رد غير متوقع من سكربت الإجازات (" + r.status + ")" }, 502); }
    if (out && out.ok) cache[action] = { at: Date.now(), body: out };
    return json(out);
  } catch (e) {
    return json({ ok: false, error: "تعذر الوصول لسكربت الإجازات: " + String((e as Error)?.message ?? e) }, 502);
  }
});
