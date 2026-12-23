// دالة Supabase الوسيطة «carelink»: صفحة «كير لينك» ← سكربت شيت OPD Services Responses (CareLink.gs)
// نفس ربط «eservices» (رابط السكربت والمفتاح السري في opd_eservices_link). بيانات مرضى الأولوية تبقى في الشيت.
// الصلاحية: cl_staff أو cl_supervisor أو المدير (opd_cl_role): clList / clAdd / clEdit / clLog.
// cl_priority_add («توثيق مريض أولوية»): clAdd فقط، وما يشوف القائمة.
// الاستيراد من جهاز البيت (carelink_upload.py) بالترويسة x-import-key = OVERDUE_IMPORT_KEY: clKeys / clImport فقط. (20 ديسمبر 2026)
// clImportAdaa: مرضى فوق 65 من ملف أداء الأسبوعي (kpis/adaa-calc.js) بجلسة المدير فقط، مرضى بدون مواعيد، المصدر «أداء». (23 ديسمبر 2026)
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json" } });
const ACTIONS = ["clList", "clAdd", "clEdit", "clLog"];
const PUBLIC_KEY = "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs";
function serviceKey(): string {
  try {
    const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    const k = keys.default ?? Object.values(keys)[0];
    if (k) return String(k);
  } catch { /* تجاهل */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}

const admin = () => createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false } });
async function script(payload: Record<string, unknown>) {
  const link = await admin().from("opd_eservices_link").select("script_url, secret").eq("id", 1).maybeSingle();
  const url = link.data?.script_url, secret = link.data?.secret;
  if (!url || !secret) return { ok: false, error: "الربط مع سكربت الشيت غير مكتمل" };
  const r = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "text/plain;charset=utf-8" },
    body: JSON.stringify({ ...payload, secret }),
    redirect: "follow",
    signal: AbortSignal.timeout(110000),
  });
  const text = await r.text();
  try { return JSON.parse(text); } catch { return { ok: false, error: "رد غير متوقع من سكربت الشيت (" + r.status + ")" }; }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ ok: false, error: "method" }, 405);
  const importKey = req.headers.get("x-import-key");
  if (importKey) {
    const expected = Deno.env.get("OVERDUE_IMPORT_KEY") ?? "";
    if (expected.length < 32 || importKey !== expected) return json({ ok: false, error: "invalid_key" }, 401);
    let b: Record<string, unknown> = {};
    try { b = await req.json(); } catch { b = {}; }
    if (b.action !== "clKeys" && b.action !== "clImport") return json({ ok: false, error: "import_only" }, 403);
    try {
      const out = await script({ action: b.action, file: b.file, actor: "المهمة المسائية" });
      if (out?.ok && b.action === "clImport") {
        const d = out.data ?? {};
        await admin().from("opd_audit_log").insert({ action: "carelink_import", detail: { added: d.added, appts: d.appts, loaded: d.loaded } });
      }
      return json(out, out?.ok ? 200 : 502);
    } catch (e) {
      return json({ ok: false, error: "تعذر الوصول لسكربت الشيت: " + String((e as Error)?.message ?? e) }, 502);
    }
  }
  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return json({ ok: false, error: "not_signed_in" }, 401);

  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY") ?? PUBLIC_KEY, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false },
  });
  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { body = {}; }
  const action = String(body.action);
  if (action === "clImportAdaa") {
    if ((await sb.rpc("opd_kpi_is_admin")).data !== true) return json({ ok: false, error: "not_authorized" }, 403);
    const raw = Array.isArray(body.patients) ? body.patients : [];
    if (raw.length > 5000) return json({ ok: false, error: "عدد كبير غير متوقع" }, 400);
    const patients = raw.map((p: Record<string, unknown>) => ({ nid: String(p?.nid ?? "").replace(/\D/g, ""), name: String(p?.name ?? "").slice(0, 120), mobile: String(p?.mobile ?? "").replace(/\D/g, "").slice(0, 10), dob: String(p?.dob ?? "").slice(0, 10) }))
      .filter((p) => /^[12]\d{9}$/.test(p.nid) && p.name);
    try {
      const out = await script({ action: "clImport", file: { source: "أداء", patients, appts: [], removed: [] }, actor: "مهمة أداء الأسبوعية" });
      if (out?.ok) { const d = out.data ?? {}; await admin().from("opd_audit_log").insert({ action: "carelink_import_adaa", detail: { sent: patients.length, added: d.added, tagged: d.tagged } }); }
      return json(out, out?.ok ? 200 : 502);
    } catch (e) {
      return json({ ok: false, error: "تعذر الوصول لسكربت الشيت: " + String((e as Error)?.message ?? e) }, 502);
    }
  }
  if (!ACTIONS.includes(action)) return json({ ok: false, error: "unknown_action" }, 400);

  const role = (await sb.rpc("opd_cl_role")).data;
  const addOnly = !role && (await sb.rpc("opd_has_perm", { p: "cl_priority_add" })).data === true;
  if (!role && !(addOnly && action === "clAdd")) return json({ ok: false, error: "not_authorized" }, 403);

  const who = await sb.auth.getUser();
  const uid = who.data.user?.id;
  if (!uid) return json({ ok: false, error: "not_signed_in" }, 401);
  const mem = await sb.rpc("opd_my_full_name");
  const actor = String(mem.data ?? "").trim() || String(who.data.user?.email ?? "");
  try {
    // الحقول المسموحة فقط من المتصفح
    const pick = (k: string) => body[k];
    const out = await script({ action, actor, ref: pick("ref"), name: pick("name"), nid: pick("nid"), mobile: pick("mobile"), fileNo: pick("fileNo"), dob: pick("dob"),
      city: pick("city"), note: pick("note"), cats: pick("cats"), status: pick("status"), type: pick("type"), details: pick("details"), date: pick("date") });
    if (out && out.ok && out.data) out.data.role = role;
    return json(out);
  } catch (e) {
    return json({ ok: false, error: "تعذر الوصول لسكربت الشيت: " + String((e as Error)?.message ?? e) }, 502);
  }
});

