// دالة Supabase «scvacant»: الغرف الشاغرة لصفحة «طلبات تشغيل العيادات» (24 ديسمبر 2026)
// 1) تقرأ الإجازات من سكربت الإجازات مرة كل 10 دقائق على الأكثر (القفل في القاعدة) وتحفظ الرقم والتاريخين فقط.
// 2) ترجع الشواغر بدون أسماء، وبرمز دخول صحيح فقط (HMAC، يتحقق منه opd_sc_vacant). بدون رمز: تحديث فقط.
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json" } });
function serviceKey(): string {
  try {
    const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    const k = keys.default ?? Object.values(keys)[0];
    if (k) return String(k);
  } catch { /* تجاهل */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}
const iso = (s: unknown) => String(s ?? "").replace(/\//g, "-");

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ message: "METHOD" }, 405);
  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { body = {}; }
  const tok = typeof body.p_tok === "string" ? body.p_tok.slice(0, 200) : "";
  const db = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false } });

  try {
    if ((await db.rpc("opd_sc_leaves_claim")).data === true) {
      const link = await db.from("opd_doctor_leave_link").select("script_url, secret").eq("id", 1).maybeSingle();
      const r = await fetch(link.data!.script_url, {
        method: "POST",
        headers: { "Content-Type": "text/plain;charset=utf-8" },
        body: JSON.stringify({ secret: link.data!.secret, action: "list" }),
        redirect: "follow",
        signal: AbortSignal.timeout(40000),
      });
      const out = await r.json();
      if (!out?.ok || !Array.isArray(out.items)) throw new Error("list");
      const rows = out.items
        .filter((x: Record<string, unknown>) => x.current && x.status === "DONE" && x.type !== "إلغاء" && x.emp)
        .map((x: Record<string, unknown>) => ({ emp: String(x.emp), from: iso(x.from), to: iso(x.to) }));
      const put = await db.rpc("opd_sc_leaves_put", { p: rows });
      if (put.error) throw new Error(put.error.message);
    }
  } catch (e) { console.error("leaves sync:", String((e as Error)?.message ?? e)); }

  if (!tok) return json({ ok: true });
  const v = await db.rpc("opd_sc_vacant", { p_tok: tok });
  if (v.error) return json({ message: /SESSION/.test(v.error.message) ? "SESSION" : "SERVER" }, 400);
  return json(v.data);
});
