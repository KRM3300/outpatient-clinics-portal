// دالة Supabase «esgate»: سكربت المراجعين والمساعد -> جداول opd_es_* مباشرة (Verify JWT off، والتحقق بمفتاح السكربت السري)
// الإجراءات: submit (طلب جديد)، byNid (طلبات مراجع للمساعد)، export (تحديث الشيت آخر اليوم)، import وcheck وlive (النقل والمطابقة والتشغيل). ما تُستدعى من المتصفح.
import { createClient } from "jsr:@supabase/supabase-js@2";

const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
function serviceKey(): string {
  try {
    const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    const k = keys.default ?? Object.values(keys)[0];
    if (k) return String(k);
  } catch { /* تجاهل */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}
async function same(a: string, b: string) {
  const h = async (s: string) => new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)));
  const [x, y] = await Promise.all([h(a), h(b)]);
  let d = 0;
  for (let i = 0; i < x.length; i++) d |= x[i] ^ y[i];
  return d === 0;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ ok: false, error: "method" }, 405);
  let b: Record<string, unknown> = {};
  try { b = await req.json(); } catch { return json({ ok: false, error: "bad_request" }, 400); }
  const db = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false } });
  const link = await db.from("opd_eservices_link").select("secret").eq("id", 1).maybeSingle();
  if (link.error) return json({ ok: false, error: "unavailable" }, 503);
  if (!link.data?.secret || !(await same(String(b.secret ?? ""), link.data.secret))) return json({ ok: false, error: "unauthorized" }, 401);

  const r = b.action === "submit" ? await db.rpc("opd_es_submit", { p: b.data ?? {} })
    : b.action === "byNid" ? await db.rpc("opd_es_by_nid", { p_nid: String(b.nid ?? ""), p_days: 90 })
    : b.action === "export" ? await db.rpc("opd_es_export", { p_since: String(b.since ?? "") })
    : b.action === "import" ? await db.rpc("opd_es_import", { p: b.data ?? {} })
    : b.action === "check" ? await db.rpc("opd_es_check")
    : b.action === "live" ? await db.rpc("opd_es_go_live", { p_live: b.on === true })
    : null;
  if (!r) return json({ ok: false, error: "unknown_action" }, 400);
  // 503 = السكربت يحفظ الطلب «معلّق» ويعيد إرساله بنفس المفتاح
  if (r.error) { console.log(String(b.action) + ": " + r.error.code); return json({ ok: false, error: "unavailable" }, 503); }
  return json(b.action === "submit" ? r.data : { ok: true, data: r.data });
});
