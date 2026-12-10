// دالة Supabase «botkpi»: تستقبل أرقام المساعد الذكي اليومية وتحفظها في لوحة المؤشرات (10 ديسمبر 2026).
// - المصادقة: الترويسة x-bot-kpi-key، تُقارن بصمتها SHA-256 مع opd_botkpi_link.key_hash. المفتاح نفسه ما يُحفظ هنا.
// - الجسم: { rows: [ { date: "YYYY-MM-DD", unique, interactions, answered, unknown, escalated, links,
//            renew, modify, cancel, inquiry, phone, proof, ops, status_ok, incomplete, blocked } ] }  أرقام فقط.
// - كل يوم صف واحد في opd_kpi_reports (report_type 'other'، summary.kind 'assistant')، وإعادة الإرسال تستبدل نفس اليوم.
// - Verify JWT = off (المصادقة بالمفتاح).
import { createClient } from "jsr:@supabase/supabase-js@2";

const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
const FIELDS = ["unique", "interactions", "answered", "unknown", "escalated", "links", "renew", "modify", "cancel", "inquiry", "phone", "proof", "ops", "status_ok", "incomplete", "blocked"];
const OWNER = "32b73b9b-ec97-42d2-be51-7d37c865dccc"; // حساب المدير (رافع التقارير)
function serviceKey(): string {
  try {
    const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    const k = keys.default ?? Object.values(keys)[0];
    if (k) return String(k);
  } catch { /* تجاهل */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}
async function sha256(s: string) {
  const b = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ ok: false, error: "POST only" }, 405);
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false } });
  const key = req.headers.get("x-bot-kpi-key") ?? "";
  const link = await admin.from("opd_botkpi_link").select("key_hash").eq("id", 1).maybeSingle();
  const want = link.data?.key_hash;
  if (!want || key.length < 32 || (await sha256(key)) !== want) return json({ ok: false, error: "unauthorized" }, 401);

  let body: { rows?: Record<string, unknown>[] } = {};
  try { body = await req.json(); } catch { return json({ ok: false, error: "bad json" }, 400); }
  const rows = Array.isArray(body.rows) ? body.rows.slice(0, 400) : [];
  if (!rows.length) return json({ ok: false, error: "no rows" }, 400);

  let saved = 0;
  const bad: string[] = [];
  for (const r of rows) {
    const d = String(r.date ?? "");
    if (!/^\d{4}-\d{2}-\d{2}$/.test(d) || d < "2026-11-01" || d > new Date(Date.now() + 2 * 864e5).toISOString().slice(0, 10)) { bad.push(d || "?"); continue; }
    const m: Record<string, number> = {};
    for (const f of FIELDS) {
      const v = r[f];
      if (v === null || v === undefined || v === "") continue;
      const n = Number(v);
      if (!Number.isFinite(n) || n < 0 || n > 1e6) continue;
      m[f] = Math.round(n);
    }
    if (!Object.keys(m).length) { bad.push(d); continue; }
    const old = await admin.from("opd_kpi_reports").select("id").eq("report_type", "other").eq("period_from", d).eq("period_to", d).eq("summary->>kind", "assistant");
    const ins = await admin.from("opd_kpi_reports").insert({ report_type: "other", title: "المساعد الذكي — " + d, period_from: d, period_to: d, summary: { kind: "assistant", metrics: m, items: [] }, file_path: "", uploaded_by: OWNER });
    if (ins.error) return json({ ok: false, error: ins.error.message, saved }, 500);
    for (const o of old.data ?? []) await admin.from("opd_kpi_reports").delete().eq("id", o.id);
    saved++;
  }
  return json({ ok: true, saved, skipped: bad });
});
