// دالة Supabase «card»: رابط بطاقة الموعد للمراجع (23 ديسمبر 2026)
// POST (جلسة موظف له opd_card_can): يرفع صورة البطاقة لمخزن appt-cards الخاص ويرجع رابطاً قصيراً برمز عشوائي.
//   الرابط ينتهي بعد يوم الموعد بيوم (منتصف ليل الرياض)، والصور المنتهية تنحذف مع كل رفع جديد.
// GET ?k=رمز (عام): يرجع رابط عرض مؤقت للصورة (دقيقتين) ويسجّل أول فتح. صفحة c/ في المنصة هي اللي تناديه (البوتات ما تشغّل JS فما تُحسب فتح).
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" } });
const PUBLIC_KEY = "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs";
const PAGE = "https://krm3300.github.io/outpatient-clinics-portal/c/?k=";
const BUCKET = "appt-cards";
function serviceKey(): string {
  try { const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}"); const k = keys.default ?? Object.values(keys)[0]; if (k) return String(k); } catch { /* تجاهل */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}
const admin = () => createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false } });
const ALPHA = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789";
function token(n = 10): string { const b = crypto.getRandomValues(new Uint8Array(n)); return [...b].map((x) => ALPHA[x % ALPHA.length]).join(""); }
function expiry(date: string): { exp: Date; d: string | null } {
  const now = Date.now();
  if (/^\d{4}-\d{2}-\d{2}$/.test(date)) {
    // نهاية اليوم التالي للموعد بتوقيت الرياض = (الموعد + 2 يوم) 00:00 الرياض = (الموعد + 1) 21:00 UTC
    const t = Date.parse(date + "T21:00:00Z") + 864e5;
    if (t > now + 3600e3 && t < now + 400 * 864e5) return { exp: new Date(t), d: date };
  }
  return { exp: new Date(now + 2 * 864e5), d: null };
}
async function purge(a: ReturnType<typeof admin>) {
  const old = await a.from("opd_card_links").select("token, path").lt("expires_at", new Date().toISOString()).limit(50);
  const rows = old.data ?? [];
  if (!rows.length) return;
  await a.storage.from(BUCKET).remove(rows.map((r) => r.path));
  await a.from("opd_card_links").delete().in("token", rows.map((r) => r.token));
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const a = admin();
  if (req.method === "GET") {
    const k = new URL(req.url).searchParams.get("k") ?? "";
    if (!/^[A-Za-z0-9]{8,16}$/.test(k)) return json({ ok: false, error: "bad" }, 400);
    const r = await a.from("opd_card_links").select("path, expires_at, opened_at, open_count, appt_date").eq("token", k).maybeSingle();
    if (!r.data || Date.parse(r.data.expires_at) < Date.now()) return json({ ok: false, error: "expired" }, 404);
    const s = await a.storage.from(BUCKET).createSignedUrl(r.data.path, 120);
    if (s.error || !s.data) return json({ ok: false, error: "expired" }, 404);
    await a.from("opd_card_links").update({ opened_at: r.data.opened_at ?? new Date().toISOString(), open_count: (r.data.open_count ?? 0) + 1 }).eq("token", k);
    return json({ ok: true, img: s.data.signedUrl, date: r.data.appt_date });
  }
  if (req.method !== "POST") return json({ ok: false, error: "method" }, 405);
  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return json({ ok: false, error: "not_signed_in" }, 401);
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY") ?? PUBLIC_KEY, { global: { headers: { Authorization: auth } }, auth: { persistSession: false } });
  if ((await sb.rpc("opd_card_can")).data !== true) return json({ ok: false, error: "not_authorized" }, 403);
  const who = await sb.auth.getUser();
  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { body = {}; }
  const img = String(body.img ?? "").replace(/^data:image\/jpeg;base64,/, "");
  if (!img || img.length > 2_700_000) return json({ ok: false, error: "صورة البطاقة غير صحيحة" }, 400);
  let bytes: Uint8Array;
  try { bytes = Uint8Array.from(atob(img), (c) => c.charCodeAt(0)); } catch { return json({ ok: false, error: "صورة البطاقة غير صحيحة" }, 400); }
  if (bytes[0] !== 0xff || bytes[1] !== 0xd8) return json({ ok: false, error: "صورة البطاقة غير صحيحة" }, 400);
  const { exp, d } = expiry(String(body.date ?? ""));
  const t = token(), path = t + ".jpg";
  const up = await a.storage.from(BUCKET).upload(path, bytes, { contentType: "image/jpeg", upsert: false });
  if (up.error) return json({ ok: false, error: "تعذر رفع البطاقة" }, 502);
  const ins = await a.from("opd_card_links").insert({ token: t, path, msg_key: String(body.key ?? "").slice(0, 200) || null, appt_date: d, expires_at: exp.toISOString(), created_by: who.data.user?.id ?? null });
  if (ins.error) { await a.storage.from(BUCKET).remove([path]); return json({ ok: false, error: "تعذر حفظ الرابط" }, 502); }
  try { await purge(a); } catch { /* التنظيف ما يوقف الإرسال */ }
  return json({ ok: true, url: PAGE + t, expires: exp.toISOString() });
});
